//! A core of samples/cardgame-workflow that is played in several languages (spec §10.5,
//! §11.1.9): the moments' values and the cards' forms in the story's lines, the game's own
//! strings, and what a player sees who changes the language while the story runs.

const std = @import("std");
const testing = std.testing;
const kreate = @import("kreate");
const cardgame = @import("cardgame-workflow");
const load_embedded = @import("card_texts.zig").load_embedded;
const make_dev_of = @import("languages.zig").make_dev_of;

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const CardKind = cardgame.CardKind;

/// The rules of the core aren't at work here: every extern gives its fallback of host.krt.
const Game = struct {};
const Bound = cardgame.Bound(*Game, struct {});

fn bound_of(arena: std.mem.Allocator, game: *Game) !*Bound {
    const linked = try load_embedded(arena);
    const bound = try arena.create(Bound);
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try bound.init(game, linked, try arena.alignedAlloc(u8, alignment, bytes));
    return bound;
}

test "§9.5: an attempt's miles and stops print as each language writes them" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var game: Game = .{};
    const bound = try bound_of(arena, &game);

    const Case = struct { cardgame.Language, []const u8 };
    for ([_]Case{
        .{ .en, "Hollis writes in his ledger: 3.5 miles, fight, rest." },
        .{ .de, "Hollis schreibt in sein Buch: 3,5 Meilen, Kampf, Rast." },
    }) |case| {
        const language, const ledger = case;
        try bound.set_language(language);
        try testing.expectEqual(.started, try bound.happen(.attempt_lost, .{
            .miles = 3.5,
            .stops = .initMany(&.{ .rest, .fight }),
        }));
        _ = try bound.story.step();
        const output = &bound.story.run.output;
        try testing.expectEqual(2, output.lines_count);
        try testing.expectEqualStrings(ledger, output.text_of(output.lines[1].text));
        try testing.expect(bound.story.idle());
    }
}

test "§10.1.7: every card has the forms that a translated line may need, in both languages" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var game: Game = .{};
    const bound = try bound_of(arena, &game);

    var words: [64]u64 = undefined;
    for (std.enums.values(cardgame.Language)) |language| {
        try bound.set_language(language);
        inline for (comptime std.enums.values(CardKind)) |kind| {
            // A new card without its line in grammar.ziggy, or without its German, stops here.
            inline for (.{ ".accusative", ".its" }) |form| {
                var heap: kreate.Heap = .{ .words = &words };
                const path = "grammar." ++ @tagName(kind) ++ form;
                const found = try bound.story.get_value(path, &heap);
                const text = heap.text_bytes((found orelse return error.TestNoForm).text);
                try testing.expect(text.len > 0);
                const english = std.mem.startsWith(u8, text, "the ") or
                    std.mem.eql(u8, text, "its");
                try testing.expectEqual(language == .en, english);
            }
        }
    }
}

test "§18.15: the core shows the game's own strings in the story's language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var game: Game = .{};
    const bound = try bound_of(arena_state.allocator(), &game);
    const Hud = cardgame.data.ui.Ui.Hud;
    const purse: Hud.Gold = .{ .amount = 12 };
    const last: Hud.Candles = .{ .amount = 1, .last = true };

    const Case = struct { cardgame.Language, []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ .en, "Your deck", "12 gold", "Last candle" },
        .{ .de, "Dein Stapel", "12 Gold", "Letzte Kerze" },
        // Austria has a word of its own for the deck, and the rest from the German.
        .{ .de_AT, "Dein Stoß", "12 Gold", "Letzte Kerze" },
    }) |case| {
        const language, const deck, const gold, const candle = case;
        try bound.set_language(language);
        try testing.expectEqualStrings(deck, bound.text(.ui, .menu, .deck));
        var rendered: kreate.Rendered = .{};
        const texts = bound.texts();
        try texts.render(.ui, .hud, .gold, purse, &rendered);
        try testing.expectEqualStrings(gold, rendered.text());
        try testing.expectEqual(0, rendered.spans().len);
        // The last candle is a keyword, which the core draws in its own colour.
        try texts.render(.ui, .hud, .candles, last, &rendered);
        try testing.expectEqualStrings(candle, rendered.text());
        try testing.expectEqualStrings("keyword", rendered.spans()[0].style);
    }
}

/// The menu's titles, a line each.
fn titles_of(bound: *Bound, buffer: []u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    const menu = &bound.story.run.menu;
    for (bound.story.offered()) |option| {
        try writer.print("{s}\n", .{menu.text_of(menu.lines[option.title].text)});
    }
    return writer.buffered();
}

test "§10.5: the player changes the language at a menu, and goes on where they were" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var game: Game = .{};
    const bound = try bound_of(arena_state.allocator(), &game);
    var buffer: [256]u8 = undefined;
    try bound.start(.@"map.campfire");
    _ = try bound.story.step();
    const before = try bound.story.state_hash();
    try testing.expectEqualStrings("Rest by the fire\nWalk on\n", try titles_of(bound, &buffer));
    const key = bound.story.offered()[1].key;

    try bound.set_language(.de);
    try testing.expectEqualStrings("Am Feuer rasten\nWeitergehen\n", try titles_of(bound, &buffer));
    // An option's key, which a replay keeps, is no text; nor is anything in the state.
    try testing.expectEqual(key, bound.story.offered()[1].key);
    try testing.expectEqual(before, try bound.story.state_hash());
    try bound.story.pick(1);
    _ = try bound.story.step();
    try testing.expect(bound.story.idle());
}

test "§10.5: a game saved in German goes on in Austrian German, or in English" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var game: Game = .{};
    const german = try bound_of(arena, &game);
    try german.set_language(.de);
    try german.start(.@"map.moth_glade");
    _ = try german.story.step();
    var saved: std.Io.Writer.Allocating = .init(arena);
    try german.story.save_state(&saved.writer);

    const Case = struct { cardgame.Language, []const u8 };
    for ([_]Case{
        .{ .en, "The glowing moth settles on your deck." },
        .{ .de_AT, "Die leuchtende Motte lässt sich auf deinem Stoß nieder." },
    }) |case| {
        const language, const settles = case;
        const other = try bound_of(arena, &game);
        try other.set_language(language);
        // A save says nothing of a language: the game's settings do.
        const loaded = try other.story.load_state(saved.written(), &.{});
        try testing.expectEqual(0, loaded.dropped_count);
        try testing.expectEqual(language, other.language());
        try other.story.pick(0);
        _ = try other.story.step();
        const output = &other.story.run.output;
        try testing.expectEqualStrings(settles, output.text_of(output.lines[0].text));
    }
}

test "§11.1.9: the core counts a card by the forms of its entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var game: Game = .{};
    const bound = try bound_of(arena_state.allocator(), &game);
    const Case = struct { cardgame.Language, i32, []const u8 };
    for ([_]Case{
        .{ .en, 1, "owl" },
        .{ .en, 3, "owls" },
        .{ .de, 1, "Eule" },
        .{ .de, 3, "Eulen" },
        .{ .de_AT, 3, "Eulen" },
    }) |case| {
        const language, const count, const expected = case;
        try bound.set_language(language);
        var words: [64]u64 = undefined;
        var heap: kreate.Heap = .{ .words = &words };
        const form = try bound.story.plural_of(.{ .whole = count }, "cards.owl.plural", &heap);
        try testing.expectEqualStrings(expected, heap.text_bytes(form.?.text));
    }
}

/// A copy of the sample that a test may write to, and the watcher that a dev build keeps on it.
const Desk = struct {
    temporary: testing.TmpDir,
    watcher: kreate.Watcher,

    const folder = "cardgame-workflow";
    const options: kreate.WatcherOptions = .{ .events = false, .catalogs = true };

    fn init(desk: *Desk) !void {
        desk.temporary = testing.tmpDir(.{});
        errdefer desk.temporary.cleanup();
        const io = testing.io;
        var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
        defer samples.close(io);
        var shipped: kreate.Watcher = try .init(testing.allocator, io, samples, folder, options);
        defer shipped.deinit();
        for (shipped.files()) |file| try desk.save(file.path, file.bytes);
        desk.watcher = try .init(testing.allocator, io, desk.temporary.dir, folder, options);
        std.debug.assert(desk.watcher.files().len == shipped.files().len);
    }

    fn deinit(desk: *Desk) void {
        desk.watcher.deinit();
        desk.temporary.cleanup();
    }

    fn save(desk: *Desk, path: []const u8, bytes: []const u8) !void {
        var story = try desk.temporary.dir.createDirPathOpen(testing.io, folder, .{});
        defer story.close(testing.io);
        if (std.fs.path.dirnamePosix(path)) |parent| try story.createDirPath(testing.io, parent);
        try story.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    /// The change of the last save, once it is quiet.
    fn settle(desk: *Desk) !kreate.WatcherChange {
        var now: std.Io.Timestamp = .now(testing.io, .awake);
        for (0..10) |_| {
            now = now.addDuration(.fromMilliseconds(100));
            if (try desk.watcher.poll_at(now)) |change| return change;
        }
        return error.TestNoChange;
    }
};

test "§11.3.7: a translation saved while the game runs shows at once" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var desk: Desk = undefined;
    try desk.init();
    defer desk.deinit();
    const first = try make_dev_of(Bound, arena, desk.watcher.files());
    try testing.expectEqualSlices(u8, cardgame.packs.de_AT, first.packs.get(.de_AT).?);
    var game: Game = .{};
    var bound: Bound = undefined;
    const bytes: usize = @intCast(try Bound.memory_bytes_with(first.linked, first.packs));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    try bound.init_with(&game, first.linked, first.packs, memory);
    try bound.set_language(.de);
    try testing.expectEqualStrings("Aufbrechen", bound.text(.ui, .menu, .walk));

    const catalog = desk.watcher.bytes_of("l10n/de.po").?;
    try desk.save("l10n/de.po", try std.mem.replaceOwned(
        u8,
        arena,
        catalog,
        "\"Aufbrechen\"",
        "\"Losgehen\"",
    ));
    const change = try desk.settle();
    try testing.expectEqual(1, change.changed.len);
    try testing.expectEqualStrings("l10n/de.po", change.changed[0]);
    const second = try make_dev_of(Bound, arena, change.files);
    const again: usize = @intCast(
        try bound.reload_memory_bytes_with(second.linked, second.packs),
    );
    const block = try arena.alignedAlloc(u8, alignment, again);
    const reloaded = try bound.reload_with(second.linked, second.packs, block, &.{});
    try testing.expect(!reloaded.dropped_language);
    try testing.expectEqual(.de, bound.language());
    try testing.expectEqualStrings("Losgehen", bound.text(.ui, .menu, .walk));
}
