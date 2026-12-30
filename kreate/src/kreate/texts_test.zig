//! Rendered text templates (texts.zig, spec §3.6.11, §11.1.11): each form, each error of
//! §13.3.11, the same text and spans as a printed line with the same forms, and a story that
//! renders in the middle of a step.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate_data = @import("kreate_data");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");
const texts_module = @import("texts.zig");

const Entry = compiler.story_files.Entry;
const Linked = compiler.story_linked.Linked;
const Rendered = texts_module.Rendered;
const Slot = texts_module.Slot;
const Story = story_module.Story;
const Texts = texts_module.Texts;

const schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: text
    \\    nickname: ?bytes,
    \\    /// kreate: plural
    \\    plural: ?[]bytes,
    \\    /// kreate: item CardKind
    \\    friend: any,
    \\    /// kreate: template CardText
    \\    rules: ?bytes,
    \\
    \\    struct CardText {
    \\        damage: ?int,
    \\        weight: ?float,
    \\        burns: ?bool,
    \\        player: ?bytes,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\    }
    \\}
    \\
;

/// A story whose owl has the rules text `rules`, and whose script is `script`.
fn link_with(arena: std.mem.Allocator, rules: []const u8, script: []const u8) !*const Linked {
    var document: std.Io.Writer.Allocating = .init(arena);
    try document.writer.writeAll(
        \\{
        \\    "fox": .{ .name = "Fox", .friend = .owl },
        \\    "owl": .{
        \\        .name = "Owl",
        \\        .plural = ["owl", "owls"],
        \\        .friend = .fox,
        \\        .rules =
        \\
    );
    var lines = std.mem.splitScalar(u8, rules, '\n');
    while (lines.next()) |line| try document.writer.print("\\\\{s}\n", .{line});
    try document.writer.writeAll(", },\n}\n");
    return kreate_testing.link(arena, &.{
        .{ .path = "cards.ziggy", .bytes = document.written() },
        .{ .path = "cards.ziggy-schema", .bytes = schema },
        .{ .path = "mood.krt", .bytes = "enum Mood: .loud, .soft\n" },
        .{ .path = "story.krt", .bytes = script },
    });
}

/// A text and its spans, ` {0-3 loud}`, or the error and the slot it is about.
fn outcome(
    arena: std.mem.Allocator,
    texts: *const Texts,
    path: []const u8,
    slots: []const Slot,
) ![]const u8 {
    var rendered: Rendered = .{};
    texts.render(path, slots, &rendered) catch |failure| {
        try testing.expectEqualStrings("", rendered.text());
        try testing.expectEqual(0, rendered.spans().len);
        return std.fmt.allocPrint(arena, "error {t} {s}", .{ failure, rendered.slot });
    };
    try testing.expectEqualStrings("", rendered.slot);
    var text: std.Io.Writer.Allocating = .init(arena);
    try text.writer.writeAll(rendered.text());
    for (rendered.spans()) |span| {
        try text.writer.print(" {{{d}-{d} {s}}}", .{ span.start, span.end, span.style });
    }
    return text.written();
}

const all_slots = [_]Slot{
    .{ .name = "damage", .value = .{ .whole = 6 } },
    .{ .name = "weight", .value = .{ .decimal = 1.5 } },
    .{ .name = "burns", .value = .{ .truth = true } },
    .{ .name = "player", .value = .{ .text = "Wren" } },
    .{ .name = "summons", .value = .{ .item = "owl" } },
};

fn expect_text(rules: []const u8, slots: []const Slot, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texts: Texts = .init(try link_with(arena, rules, ""));
    try testing.expectEqualStrings(expected, try outcome(arena, &texts, "cards.owl.rules", slots));
}

test "§3.6.11: each form prints its slot" {
    try expect_text("Deal {damage} damage.", &all_slots, "Deal 6 damage.");
    try expect_text("{weight}, {burns}, {player}", &all_slots, "1.5, true, Wren");
    try expect_text("Summon {summons.name}.", &all_slots, "Summon Owl.");
    try expect_text("{@plural(damage): one card / {damage} cards}", &all_slots, "6 cards");
    try expect_text("{damage} {@plural_of(damage, summons.plural)}", &all_slots, "6 owls");
    try expect_text("{if burns: Hot / Cold}{if not burns: , cold / , hot}", &all_slots, "Hot, hot");
    const marked = "Now or never {0-3 } {7-12 loud}";
    try expect_text("{@em: Now} or {@style(.loud): never}", &all_slots, marked);
    try expect_text("\\{a\\} \\/ \\\\", &all_slots, "{a} / \\");
    try expect_text("", &all_slots, "");
}

test "a whole number fits a float slot, and the last of a repeated slot counts" {
    const one = [_]Slot{
        .{ .name = "weight", .value = .{ .whole = 2 } },
        .{ .name = "damage", .value = .{ .whole = 6 } },
        .{ .name = "damage", .value = .{ .whole = 1 } },
    };
    try expect_text("{weight} {damage} {@plural(damage): hit / hits}", &one, "2 1 hit");
}

test "§3.6.11: lines, their breaks and their spans; one whose forms print nothing goes" {
    try expect_text(
        \\ Deal   {damage}.
        \\{if not burns: It is cold.}
        \\
        \\{@em: Now} go {if not burns: far} .
        \\{if not burns: {damage}}
    , &all_slots, "Deal 6.\n\nNow go . {9-12 }");
}

test "§13.3.11: what a render refuses" {
    const rules = "{if burns: {summons.name}}";
    const burns: Slot = .{ .name = "burns", .value = .{ .truth = true } };
    const cold: Slot = .{ .name = "burns", .value = .{ .truth = false } };
    try expect_text(rules, &.{}, "error SlotNull burns");
    try expect_text(rules, &.{burns}, "error SlotNull summons");
    const nothing: Slot = .{ .name = "summons", .value = .null };
    try expect_text(rules, &.{ burns, nothing }, "error SlotNull summons");
    // What doesn't print isn't read.
    try expect_text(rules, &.{cold}, "");
    try expect_text("{summons.nickname}", &all_slots, "error SlotNull summons");
    const fox: Slot = .{ .name = "summons", .value = .{ .item = "fox" } };
    try expect_text("{@plural_of(damage, summons.plural)}", &.{
        all_slots[0], fox,
    }, "error SlotNull summons");
    try expect_text(rules, &.{.{ .name = "mana", .value = .null }}, "error UnknownSlot mana");

    const wrong = [_]Slot{
        .{ .name = "damage", .value = .{ .decimal = 1 } },
        .{ .name = "damage", .value = .{ .truth = true } },
        .{ .name = "weight", .value = .{ .decimal = std.math.nan(f32) } },
        .{ .name = "burns", .value = .{ .whole = 1 } },
        .{ .name = "player", .value = .{ .item = "owl" } },
        .{ .name = "player", .value = .{ .text = "\xff" } },
        .{ .name = "summons", .value = .{ .text = "owl" } },
        .{ .name = "summons", .value = .{ .item = "loud" } },
        .{ .name = "summons", .value = .{ .item = "newt" } },
    };
    for (&wrong) |slot| {
        var buffer: [64]u8 = undefined;
        const expected = try std.fmt.bufPrint(&buffer, "error SlotMismatch {s}", .{slot.name});
        try expect_text(rules, &.{slot}, expected);
    }
}

test "§13.3.11: a text over 1024 bytes, in a line or in all" {
    const long: Slot = .{ .name = "player", .value = .{ .text = &@as([600]u8, @splat('a')) } };
    try expect_text("{player}{player}", &.{long}, "error TextTooLong ");
    try expect_text("{player}\n{player}", &.{long}, "error TextTooLong ");
    const exact: Slot = .{ .name = "player", .value = .{ .text = &@as([1023]u8, @splat('a')) } };
    try expect_text("{player}\n", &.{exact}, &(@as([1023]u8, @splat('a')) ++ "\n".*));
    try expect_text("{player}\na", &.{exact}, "error TextTooLong ");
}

test "§13.3.11: a path that names no text template, and one through an item" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const script = "var card = .owl\ncharacter wren\n    | Wren\nend character\n";
    const texts: Texts = .init(try link_with(arena, "Hoot.", script));
    const paths = [_][]const u8{
        "",                "cards",                  "cards.owl",         "cards.owl.name",
        "cards.fox.rules", "cards.newt.rules",       "cards.owl.rules.x", "cards.owl.power",
        "card.rules",      "wren",                   "owl.rules",         "cards..rules",
        "nowhere",         "cards.owl.friend.rules",
    };
    for (paths) |path| {
        const found = try outcome(arena, &texts, path, &.{});
        try testing.expectEqualStrings("error NoTextTemplate ", found);
    }
    const by_item = try outcome(arena, &texts, "cards.fox.friend.rules", &.{});
    try testing.expectEqualStrings("Hoot.", by_item);
}

/// Lines that a text line and a text template read alike.
const alike = [_][]const u8{
    "Deal {damage} damage.",
    "{weight} and {burns} for {player}",
    "A {summons.name}, {damage} {@plural_of(damage, summons.plural)}",
    "{@plural(damage): one / many}  {if burns:  hot /  cold } !",
    "So {if not burns: cold / {@em: very {@style(.loud): hot}}}, {@em: now}.",
    "{if not burns: cold} so {if not burns: cold} hot {if not burns: cold}",
    "{@em: {if not burns: cold}} gone {@em:  a  b }",
    "\\{ \\/ \\} \\\\ {if burns: a \\/ b}",
};

test "a template renders as a printed line with the same forms" {
    const script =
        \\var damage = 6
        \\var weight = 1.5
        \\var burns = true
        \\var player = "Wren"
        \\var summons = .owl
        \\area shop
        \\    cue hello
        \\        | {s}
        \\    end cue
        \\end area
        \\
    ;
    for (alike) |line| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const own = try std.mem.replaceOwned(u8, arena, script, "{s}", line);
        const linked = try link_with(arena, line, own);
        const story = try kreate_testing.story_of(arena, linked, .unbound);
        const printed = try kreate_testing.transcript(arena, story, "shop", &.{});
        const texts = story.texts();
        const rendered = try outcome(arena, &texts, "cards.owl.rules", &all_slots);
        const expected = try std.fmt.allocPrint(arena, "{s}\n= ran out in shop\n", .{rendered});
        try testing.expectEqualStrings(expected, printed);
    }
}

/// Whether the extern routine renders, and how often it did.
const Rendering = struct {
    renders: bool,
    count: u32 = 0,

    fn binds(context: ?*anyopaque, routine: u32) bool {
        _ = .{ context, routine };
        return true;
    }

    fn call(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const runtime.values.Value,
        heap: *const runtime.values.Heap,
    ) void {
        _ = .{ routine, arguments, heap };
        const rendering: *Rendering = @ptrCast(@alignCast(context.?));
        if (!rendering.renders) return;
        var rendered: Rendered = .{};
        story.texts().render("cards.owl.rules", &all_slots, &rendered) catch return;
        rendering.count += @intFromBool(std.mem.eql(u8, "6 Owl", rendered.text()));
    }
};

test "a render during a step, from an extern routine, changes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_with(arena, "{damage} {summons.name}",
        \\extern routine show()
        \\var coins = 1
        \\area shop
        \\    cue hello
        \\        | {@shuffle: a / b / c} {coins}
        \\        show()
        \\        coins = coins + @random(1, 100)
        \\        | {@shuffle: a / b / c} {coins}
        \\    end cue
        \\end area
        \\
    );
    var transcripts: [2][]const u8 = undefined;
    var hashes: [2]u64 = undefined;
    for (&transcripts, &hashes, [_]bool{ false, true }) |*transcript, *hash, renders| {
        var rendering: Rendering = .{ .renders = renders };
        const story = try kreate_testing.story_of(arena, linked, .{
            .context = &rendering,
            .binds_routine = Rendering.binds,
            .call_routine = Rendering.call,
        });
        transcript.* = try kreate_testing.transcript(arena, story, "shop", &.{});
        hash.* = try story.state_hash();
        try testing.expectEqual(@intFromBool(renders), rendering.count);
    }
    try testing.expectEqualStrings(transcripts[0], transcripts[1]);
    try testing.expectEqual(hashes[0], hashes[1]);
}

var fuzz_linked: ?*const Linked = null;

/// Any slots given to a template that reads them all: a text or an error, the same twice.
fn check_slots(_: void, smith: *testing.Smith) anyerror!void {
    if (fuzz_linked == null) {
        fuzz_linked = try link_with(std.heap.page_allocator, alike[2] ++ "\n" ++ alike[1] ++
            "\n" ++ alike[4], "");
    }
    const texts: Texts = .init(fuzz_linked.?);
    const names = [_][]const u8{ "damage", "weight", "burns", "player", "summons", "mana" };
    var text_buffers: [8][96]u8 = undefined;
    var buffer: [8]Slot = undefined;
    const count = smith.valueRangeAtMost(u8, 0, buffer.len);
    for (buffer[0..count], text_buffers[0..count]) |*slot, *text_buffer| {
        const text = text_buffer[0..smith.slice(text_buffer)];
        slot.* = .{
            .name = names[smith.valueRangeLessThan(u8, 0, names.len)],
            .value = switch (smith.valueRangeLessThan(u8, 0, 7)) {
                0 => .null,
                1 => .{ .truth = smith.value(bool) },
                2 => .{ .whole = smith.value(i32) },
                3 => .{ .decimal = @bitCast(smith.value(u32)) },
                4 => .{ .text = text },
                5 => .{ .item = text },
                6 => .{ .item = "fox" },
                else => unreachable,
            },
        };
    }
    var rendered: [2]Rendered = .{ .{}, .{} };
    var failures: [2]?anyerror = .{ null, null };
    for (&rendered, &failures) |*one, *failure| {
        texts.render("cards.owl.rules", buffer[0..count], one) catch |met| {
            failure.* = met;
        };
        try testing.expect(std.unicode.utf8ValidateSlice(one.text()));
        try testing.expect(failure.* == null or one.text().len == 0);
        for (one.spans()) |span| {
            try testing.expect(span.start <= span.end and span.end <= one.text().len);
        }
    }
    try testing.expectEqual(failures[0], failures[1]);
    try testing.expectEqualStrings(rendered[0].text(), rendered[1].text());
}

test "fuzz: any slots give a text or an error" {
    try testing.fuzz({}, check_slots, .{});
}

test "§3.6.9: a replacement keeps every template, and a story's texts read its other fields" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_with(arena, "Summon {summons.name}.", "");
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    const fox = "\"fox\": .{ .name = \"Fox\", .friend = .owl";
    const owl = "\"owl\": .{ .friend = .fox, .name = \"Uhu\"";
    const rules = ", .rules = \"Summon {summons.name}.\"";
    const rule = ": a replacement keeps every text template as shipped";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "{" ++ owl ++ rules ++ "}, " ++ fox ++ "} }", "" },
        .{ "{" ++ owl ++ "}, " ++ fox ++ "} }", "1:1: the text template \"Summon " ++
            "{summons.name}.\" is gone" ++ rule },
        .{ "{" ++ owl ++ ", .rules = null}, " ++ fox ++ "} }", "1:1: the text template " ++
            "\"Summon {summons.name}.\" is gone" ++ rule },
        .{ "{" ++ owl ++ ", .rules = \"Summon.\"}, " ++ fox ++ "} }", "1:52: 'rules' " ++
            "differs" ++ rule },
        .{ "{" ++ owl ++ rules ++ "}, " ++ fox ++ ", .rules = \"\"} }", "1:129: 'rules' " ++
            "has none as shipped" ++ rule },
    };
    for (cases) |case| {
        const document, const expected = case;
        const size = Story.data_memory_bytes(document.len);
        const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
        var diagnostic: kreate_data.Diagnostic = .{};
        var message: []const u8 = "";
        _ = story.set_data("cards", document, memory, &diagnostic, &.{}) catch |failure| {
            try testing.expectEqual(error.DataInvalid, failure);
            message = try std.fmt.allocPrint(arena, "{d}:{d}: {s}", .{
                diagnostic.line, diagnostic.column, diagnostic.message(),
            });
        };
        try testing.expectEqualStrings(expected, message);
    }
    const path = "cards.owl.rules";
    const own = story.texts();
    try testing.expectEqualStrings("Summon Uhu.", try outcome(arena, &own, path, &all_slots));
    const shipped: Texts = .init(linked);
    try testing.expectEqualStrings("Summon Owl.", try outcome(arena, &shipped, path, &all_slots));

    // After a reload the host makes them again.
    const changed = try link_with(arena, "Call {summons.name}.", "");
    _ = try story.clear_data("cards", &.{});
    const size = try story.reload_memory_bytes(changed);
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    _ = try story.reload(changed, try arena.alignedAlloc(u8, alignment, @intCast(size)), &.{});
    const again = story.texts();
    try testing.expectEqualStrings("Call Owl.", try outcome(arena, &again, path, &all_slots));
}
