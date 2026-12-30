//! A Zig core that plays samples/cabin in English and in German by its generated bindings
//! (spec §10.5, §11.3.3): with the packs `kreate.addStory` embeds, as a release build does,
//! and with those a dev build makes of the story's files, through a reload.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const cabin = @import("cabin");
const road = @import("road");
const stair = @import("stair");
const cardgame = @import("cardgame-workflow");

const Allocator = std.mem.Allocator;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
const steps_max = 64;

const Core = struct {
    strengthened: ?cabin.CardKind = null,

    const Host = struct {
        pub fn deck_count(_: *Core, _: cabin.CardKind) i32 {
            return 3;
        }

        /// The player's own picker, which takes no time here: the core resumes at once.
        pub fn choose_card(_: *Core, _: cabin.Purpose) void {}

        pub fn strengthen(core: *Core, kind: cabin.CardKind) void {
            core.strengthened = kind;
        }
    };
};

const Bound = cabin.Bound(*Core, Core.Host);

fn load_embedded(arena: Allocator) !*const kreate.Linked {
    const bytes: usize = @intCast(try kreate.load_memory_bytes(cabin.image()));
    const linked = try arena.create(kreate.Linked);
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    linked.* = try kreate.load_trusted(cabin.image(), memory);
    return linked;
}

fn bound_of(arena: Allocator, core: *Core, linked: *const kreate.Linked) !*Bound {
    const bound = try arena.create(Bound);
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    try bound.init(core, linked, try arena.alignedAlloc(u8, alignment, bytes));
    return bound;
}

/// Plays until the run waits for a pick or ends, and adds what it prints to `text`.
fn play(bound: *Bound, text: *std.Io.Writer) !void {
    const story = &bound.story;
    for (0..steps_max) |_| {
        const step = try story.step();
        const output = &story.run.output;
        for (output.lines[0..output.lines_count]) |line| {
            try text.print("{s}\n", .{output.text_of(line.text)});
        }
        switch (step.end) {
            .waiting => try story.@"resume"(),
            .menu => {
                const menu = &story.run.menu;
                for (story.offered()) |option| {
                    try text.print("- {s}\n", .{menu.text_of(menu.lines[option.title].text)});
                }
                return;
            },
            .finished, .ran_out => return,
        }
    }
    return error.TestUnexpectedResult;
}

test "§11.3.3: a core plays the cabin in two languages, in the same states" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try load_embedded(arena);
    var cores = [_]Core{ .{}, .{} };
    const english = try bound_of(arena, &cores[0], linked);
    const german = try bound_of(arena, &cores[1], linked);
    try german.set_language(.de);
    try testing.expectEqual(.en, english.language());
    try testing.expectEqual(.de, german.language());

    var texts = [_]std.Io.Writer.Allocating{ .init(arena), .init(arena) };
    for ([_]*Bound{ english, german }, &texts) |bound, *text| {
        bound.story.seed(3);
        try bound.set_level(.table);
        try testing.expectEqual(.started, try bound.happen(.reached_embers, .{}));
        try play(bound, &text.writer);
    }
    try testing.expectEqual(try english.story.state_hash(), try german.story.state_hash());
    for ([_]*Bound{ english, german }, &texts) |bound, *text| {
        try bound.story.pick(0);
        try play(bound, &text.writer);
    }
    try testing.expectEqual(try english.story.state_hash(), try german.story.state_hash());
    try testing.expectEqualStrings(
        \\Three strangers sit around the embers. They eye your deck.
        \\They seem friendly enough.
        \\- Let a card warm itself by the fire
        \\- Walk on
        \\Wick comes back stronger.
        \\You hold 3 Wicks now.
        \\- Walk on
        \\
    , texts[0].written());
    try testing.expectEqualStrings(
        \\Drei Fremde sitzen um die Glut. Sie beäugen deine Karten.
        \\Sie wirken ganz freundlich.
        \\- Eine Karte sich am Feuer wärmen lassen
        \\- Weitergehen
        \\Docht kommt gestärkt zurück.
        \\Du hast jetzt 3 Dochte.
        \\- Weitergehen
        \\
    , texts[1].written());
    try testing.expectEqual(.moth, cores[1].strengthened.?);

    // A marked text reads in the story's language, the decoded data in the source's.
    try testing.expectEqualStrings("Hare", english.text(.cards, .hare, .name));
    try testing.expectEqualStrings("Hase", german.text(.cards, .hare, .name));
    try testing.expectEqualStrings("Hare", german.data(.cards).hare.name);
    try german.set_language(.en);
    try testing.expectEqualStrings("Hare", german.text(.cards, .hare, .name));
    try testing.expectEqual(.en, german.language());
}

/// What a step of a story printed and offered, a line each.
fn write_step(story: *kreate.Story, writer: *std.Io.Writer) !void {
    const output = &story.run.output;
    for (output.lines[0..output.lines_count]) |line| {
        try writer.print("{s}\n", .{output.text_of(line.text)});
    }
    const menu = &story.run.menu;
    for (story.offered()) |option| {
        try writer.print("- {s}\n", .{menu.text_of(menu.lines[option.title].text)});
    }
}

/// Plays an area in English and in another language, by its first options, and checks the state
/// after each step. Whether the two printed something else.
fn play_area(arena: Allocator, both: []const *kreate.Story) !bool {
    var differs = false;
    for (0..steps_max) |_| {
        var texts = [_]std.Io.Writer.Allocating{ .init(arena), .init(arena) };
        const step = try both[0].step();
        try testing.expectEqual(step.end, (try both[1].step()).end);
        for (both, &texts) |story, *text| try write_step(story, &text.writer);
        differs = differs or !std.mem.eql(u8, texts[0].written(), texts[1].written());
        try testing.expectEqual(try both[0].state_hash(), try both[1].state_hash());
        for (both) |story| switch (step.end) {
            .waiting => try story.@"resume"(),
            .menu => try story.pick(0),
            .finished, .ran_out => {},
        };
        if (both[0].idle()) return differs;
    }
    // A room whose first option stays: the next area starts afresh.
    for (both) |story| try story.stop();
    return differs;
}

/// Plays every area of `sample` that would start, in English and in `language`, with a core of
/// its own for each.
fn play_areas(arena: Allocator, comptime sample: type, language: sample.Language) !void {
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(
        try kreate.load_memory_bytes(sample.image()),
    ));
    const linked = try kreate.load_trusted(sample.image(), memory);
    // No host: each extern gives its fallback.
    const Alone = sample.Bound(*u32, struct {});
    const bytes: usize = @intCast(try Alone.memory_bytes(&linked));
    var core: u32 = 0;
    var bounds: [2]Alone = undefined;
    for (&bounds) |*bound| {
        try bound.init(&core, &linked, try arena.alignedAlloc(u8, alignment, bytes));
        bound.story.seed(7);
    }
    try bounds[1].set_language(language);
    const both = [_]*kreate.Story{ &bounds[0].story, &bounds[1].story };
    var translated_count: u32 = 0;
    for (std.enums.values(sample.Area)) |area| {
        const would_play = try bounds[0].would_play(area);
        try testing.expectEqual(would_play, try bounds[1].would_play(area));
        if (!would_play) continue;
        for (&bounds) |*bound| try bound.start(area);
        translated_count += @intFromBool(try play_area(arena, &both));
    }
    try testing.expect(translated_count >= 4);
}

test "§10.5: every area of the translated samples goes the same way in each language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    inline for (.{ cabin, stair, cardgame }) |sample| {
        // The first language is the source's.
        for (std.enums.values(sample.Language)[1..]) |language| {
            try play_areas(arena, sample, language);
        }
    }
}

/// The files of the cabin, its German among them, as a watcher with `catalogs` gives them.
fn cabin_files(arena: Allocator) ![]kreate.File {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const source: compiler.story_walk.Source = try .open(io, samples, "cabin");
    defer source.close(io);
    const listed = try source.list(io, arena);
    const translations = try source.list_translations(io, arena);
    // `l10n/de.po` and `l10n/de/grammar.ziggy`.
    try testing.expectEqual(2, translations.len);
    const all = try std.mem.concat(arena, compiler.story_walk.Listed, &.{ listed, translations });
    const files = try arena.alloc(kreate.File, all.len);
    for (files, all) |*file, found| {
        file.* = .{ .path = found.path, .bytes = try source.read(io, arena, found.path) };
    }
    return files;
}

/// A story that a dev build linked, and the packs of its bindings `B`.
pub fn DevOf(comptime B: type) type {
    return struct { linked: *const kreate.Linked, packs: B.Packs };
}

/// Links `files` and makes the pack of each language after the source's.
pub fn make_dev_of(comptime B: type, arena: Allocator, files: []const kreate.File) !DevOf(B) {
    std.debug.assert(files.len > 0);
    var needed: u64 = kreate.link_memory_bytes_before_link(files);
    const linking = for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        break kreate.link(files, memory, &needed) catch continue;
    } else return error.TestUnexpectedResult;
    const maker = try arena.create(kreate.Packs);
    try maker.init(testing.allocator, arena, files, &linking);
    var packs: B.Packs = .initFill(null);
    for (std.enums.values(B.Packs.Key)[1..]) |language| {
        packs.set(language, try maker.pack_bytes(@tagName(language)));
    }
    return .{ .linked = linking.linked.?, .packs = packs };
}

const Dev = DevOf(Bound);

fn make_dev(arena: Allocator, files: []const kreate.File) !Dev {
    return make_dev_of(Bound, arena, files);
}

fn reload(arena: Allocator, bound: *Bound, dev: *const Dev) !kreate.Story.Reloaded {
    const bytes: usize = @intCast(try bound.reload_memory_bytes_with(dev.linked, dev.packs));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    return bound.reload_with(dev.linked, dev.packs, memory, &.{});
}

test "§11.3.7: a dev build's core keeps its language over a reload with the new packs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const files = try cabin_files(arena);
    const first = try make_dev(arena, files);
    // What is made of the files is what the build embedded.
    try testing.expectEqualSlices(u8, cabin.packs.de, first.packs.get(.de).?);
    var core: Core = .{};
    var bound: Bound = undefined;
    const bytes: usize = @intCast(try Bound.memory_bytes_with(first.linked, first.packs));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    try bound.init_with(&core, first.linked, first.packs, memory);
    try bound.set_language(.de);

    // A card's name, and a translation, are saved.
    for (files) |*file| {
        const old, const new = if (std.mem.eql(u8, file.path, "cards.ziggy"))
            .{ "\"Adder\"", "\"The adder\"" }
        else if (std.mem.eql(u8, file.path, "l10n/de.po"))
            .{ "msgstr \"Hase\"", "msgstr \"Feldhase\"" }
        else
            continue;
        file.bytes = try std.mem.replaceOwned(u8, arena, file.bytes, old, new);
    }
    const second = try make_dev(arena, files);
    const kept = try reload(arena, &bound, &second);
    try testing.expect(!kept.dropped_language);
    try testing.expectEqual(.de, bound.language());
    try testing.expectEqualStrings("Feldhase", bound.text(.cards, .hare, .name));

    // Without the new packs the embedded ones are another story's: the language is dropped.
    const plain_bytes: usize = @intCast(try bound.reload_memory_bytes(second.linked));
    const plain = try arena.alignedAlloc(u8, alignment, plain_bytes);
    const dropped = try bound.reload(second.linked, plain, &.{});
    try testing.expect(dropped.dropped_language);
    try testing.expectEqual(.en, bound.language());
    try testing.expectError(error.PackOfAnotherStory, bound.set_language(.de));
    const none: Dev = .{ .linked = second.linked, .packs = .initFill(null) };
    _ = try reload(arena, &bound, &none);
    try testing.expectError(error.PackMissing, bound.set_language(.de));
    try testing.expectEqual(null, bound.pack_source().find("de"));
}

test "§11.3.7: a story in other languages than the bindings' is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const files = try cabin_files(arena);
    for (files) |*file| {
        if (!std.mem.eql(u8, file.path, "story.ziggy")) continue;
        const before = file.bytes;
        file.bytes = try std.mem.replaceOwned(u8, arena, before, "\"de\"", "\"de\", \"fr\"");
        try testing.expect(before.len < file.bytes.len);
    }
    const dev = try make_dev(arena, files);
    var core: Core = .{};
    const bound = try bound_of(arena, &core, try load_embedded(arena));
    try testing.expectError(error.BindingsDiffer, reload(arena, bound, &dev));
    // A story that names no language has the one it is written in.
    try testing.expectEqual(1, std.enums.values(road.Language).len);
    try testing.expectEqual(.en, std.enums.values(road.Language)[0]);
}
