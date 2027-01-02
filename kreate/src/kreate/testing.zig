//! What the kreate module's tests share: stories linked from the samples or from text, and
//! a story made from one, each in memory from an arena.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const story_module = @import("story.zig");
const output_module = @import("output.zig");
const link_module = @import("link.zig");
const packs_module = @import("packs.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Output = output_module.Output;
const Linked = compiler.story_linked.Linked;
const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Pack = compiler.pack_image.Pack;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

/// The sample story at `path` under `../samples/`, linked.
pub fn link_sample(arena: std.mem.Allocator, path: []const u8) !*const Linked {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const entries = try compiler.story_walk.walk(io, arena, samples, path);
    return link(arena, entries);
}

/// A sample with the pack of a language it is translated to.
pub const Translated = struct { linked: *const Linked, code: []const u8, pack: *const Pack };

/// The sample at `path` in each language that it has a catalog of.
pub fn link_translated(arena: std.mem.Allocator, path: []const u8) ![]const Translated {
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const files = try compiler.story_walk.walk(io, arena, samples, path);
    const translations = try translations_of(arena, samples, path);
    const all = try std.mem.concat(arena, Entry, &.{ files, translations });
    const linking = try linking_of(arena, files);
    const linked = linking.linked.?;
    var translated: std.ArrayList(Translated) = .empty;
    for (linked.languages[@min(1, linked.languages.len)..]) |*language| {
        const code = language.text();
        const name = try std.fmt.allocPrint(arena, "l10n/{s}.po", .{code});
        const has_catalog = for (translations) |*file| {
            if (std.mem.eql(u8, file.path, name)) break true;
        } else false;
        if (!has_catalog) continue;
        const packs = try arena.create(packs_module.Packs);
        try packs.init(testing.allocator, arena, all, &linking);
        const pack = try load_pack(arena, linked, try packs.pack_bytes(code));
        try testing.expectEqual(0, packs.remarks.items.len);
        try translated.append(arena, .{ .linked = linked, .code = code, .pack = pack });
    }
    return translated.items;
}

/// The catalogs and the languages' data files of the sample at `path`.
pub fn translations_of(
    arena: std.mem.Allocator,
    samples: std.Io.Dir,
    path: []const u8,
) ![]const Entry {
    const source: compiler.story_walk.Source = try .open(testing.io, samples, path);
    defer source.close(testing.io);
    const listed = try source.list_translations(testing.io, arena);
    const files = try arena.alloc(Entry, listed.len);
    for (files, listed) |*file, *found| {
        file.* = .{ .path = found.path, .bytes = try source.read(testing.io, arena, found.path) };
    }
    return files;
}

/// The pack `bytes` of the story `linked`.
pub fn load_pack(arena: std.mem.Allocator, linked: *const Linked, bytes: []const u8) !*const Pack {
    const size = try compiler.pack_image.load_memory_bytes(linked, bytes);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    const pack = try arena.create(Pack);
    pack.* = try compiler.pack_image.load(linked, bytes, memory);
    return pack;
}

/// The story of `entries`, linked with `kreate.link`: a test story must link without a
/// diagnostic.
pub fn link(arena: std.mem.Allocator, entries: []const Entry) !*const Linked {
    return (try linking_of(arena, entries)).linked.?;
}

/// The link of `entries`, with what the front end keeps beside the story.
pub fn linking_of(arena: std.mem.Allocator, entries: []const Entry) !link_module.Linking {
    assert(entries.len > 0);
    var needed: u64 = link_module.memory_bytes_before_link(entries);
    // The first try sizes the link's own memory.
    for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        const linking = link_module.link(entries, memory, &needed) catch |failure|
            switch (failure) {
                error.MemoryTooSmall => continue,
            };
        if (!linking.failed()) return linking;
        var buffer: [16 * 1024]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try linking.write_diagnostics(&writer);
        std.debug.print("the test story doesn't link:\n{s}", .{writer.buffered()});
        return error.TestUnexpectedResult;
    }
    unreachable;
}

/// A new story of `linked`, bound to `host`.
pub fn story_of(arena: std.mem.Allocator, linked: *const Linked, host: Host) !*Story {
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.memory_bytes(linked)));
    const story = try arena.create(Story);
    story.* = try .init(linked, memory, host);
    return story;
}

/// A new story of the one file `story.krt` holding `source`.
pub fn story_from(arena: std.mem.Allocator, source: []const u8, host: Host) !*Story {
    const entries = try arena.dupe(Entry, &.{.{ .path = "story.krt", .bytes = source }});
    return story_of(arena, try link(arena, entries), host);
}

/// The number, truth or data value at `path`, or null: a text or a set needs a heap.
pub fn value_of(story: *const Story, path: []const u8) ?runtime.values.Value {
    var heap: runtime.values.Heap = .{ .words = &.{} };
    return story.get_value(path, &heap) catch unreachable;
}

/// The lines of `output`, a line each: `speaker [name] (tone): text #tag {span} ^pause \`.
pub fn write_lines(story: *const Story, output: *const Output, writer: *std.Io.Writer) !void {
    const tree = &story.linked.tree;
    for (output.lines[0..output.lines_count]) |line| {
        if (line.speaker != output_module.none) {
            const character = story.linked.tables.characters[line.speaker];
            const name = tree.declarations[character.declaration.to_int()].name;
            try writer.print("{s} ", .{tree.strings.get(name)});
            const shown = output.text_of(line.speaker_name);
            if (shown.len > 0) try writer.print("[{s}] ", .{shown});
        }
        if (line.tone.len > 0) try writer.print("({s}) ", .{line.tone});
        if (line.speaker != output_module.none or line.tone.len > 0) try writer.writeAll(": ");
        try writer.print("{s}", .{output.text_of(line.text)});
        for (output.tags[line.tags.start..][0..line.tags.count]) |tag| {
            try writer.print(" #{s}", .{output.text_of(tag)});
        }
        for (output.spans[line.spans.start..][0..line.spans.count]) |span| {
            try writer.print(" {{{d}-{d} {s}}}", .{ span.start, span.end, span.style });
        }
        for (output.pauses[line.pauses.start..][0..line.pauses.count]) |pause| {
            try writer.print(" ^{d}:{d}", .{ pause.at, pause.seconds });
        }
        if (line.glue) try writer.writeAll(" \\");
        try writer.writeAll("\n");
    }
}

/// A run of `story` from the area at `area_path`, written out: each step's lines, then how
/// it ended, `= finished`, `= ran out in AREA` or `= menu` and its options, and the error it
/// met. After a menu or a waiting use, the next of `picks` is played, a pick from 1 (`> 2`)
/// or 0 to resume (`> resume`), and the run goes on; it stops when none is left.
pub fn transcript(
    arena: std.mem.Allocator,
    story: *Story,
    area_path: []const u8,
    picks: []const u32,
) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    const area = story.find_area(area_path) orelse return error.TestUnexpectedResult;
    const heap: runtime.values.Heap = .{ .words = &.{} };
    story.start(area, &.{}, &heap) catch |failure| {
        try write_failure(story, writer, failure);
        return text.written();
    };
    try write_steps(story, writer, picks);
    return text.written();
}

/// The steps of the run `story` has started, written out as `transcript` does.
pub fn write_steps(story: *Story, writer: *std.Io.Writer, picks: []const u32) !void {
    var next: u32 = 0;
    for (0..picks.len + 1) |_| {
        const step = story.step() catch |failure| {
            try write_lines(story, &story.run.output, writer);
            try write_failure(story, writer, failure);
            return;
        };
        try write_lines(story, &story.run.output, writer);
        switch (step.end) {
            .menu => try write_menu(story, writer),
            .waiting => try write_use(story, writer),
            .finished => try writer.writeAll("= finished\n"),
            .ran_out => {
                const tree = &story.linked.tree;
                const declaration = story.linked.tables.areas[step.area].declaration.to_int();
                const name = tree.strings.get(tree.declarations[declaration].name);
                try writer.print("= ran out in {s}\n", .{name});
            },
        }
        if (story.idle()) return;
        // A refused pick leaves the menu waiting for the next.
        while (next < picks.len) {
            const place = picks[next];
            next += 1;
            if (place == 0) {
                try writer.writeAll("> resume\n");
            } else {
                try writer.print("> {d}\n", .{place});
            }
            const played = if (place == 0) story.@"resume"() else story.pick(place - 1);
            played catch |failure| {
                try writer.print("= error {t}\n", .{failure});
                continue;
            };
            break;
        } else return;
    }
}

/// `= error Name`, and for a run-time error where it happened, `in market.stall`, and the
/// events it dropped.
pub fn write_failure(story: *const Story, writer: *std.Io.Writer, failure: anyerror) !void {
    try writer.print("= error {t}", .{failure});
    if (story.fault) |fault| {
        if (fault.place != .none) {
            try writer.writeAll(" in ");
            try story.write_place(fault.place, writer);
        }
        if (fault.events_dropped > 0) {
            try writer.print(", {d} events dropped", .{fault.events_dropped});
        }
    }
    try writer.writeAll("\n");
}

/// What waits in `story`'s run, written as `write_steps` writes it, then the run played on
/// with `picks` as `write_steps` plays them: a load's run goes on as the saved one would.
pub fn play_on(story: *Story, writer: *std.Io.Writer, picks: []const u32) !void {
    if (story.idle()) return writer.writeAll("= idle\n");
    const run = &story.run;
    if (!run.waiting and !run.use_waiting) return write_steps(story, writer, picks);
    if (run.use_waiting) try write_use(story, writer) else try write_menu(story, writer);
    if (picks.len == 0) return;
    const place = picks[0];
    if (place == 0) {
        try writer.writeAll("> resume\n");
        try story.@"resume"();
    } else {
        try writer.print("> {d}\n", .{place});
        try story.pick(place - 1);
    }
    return write_steps(story, writer, picks[1..]);
}

/// `= waiting name(arguments)`.
fn write_use(story: *const Story, writer: *std.Io.Writer) !void {
    const use = story.waiting_use().?;
    const tree = &story.linked.tree;
    const declaration = story.linked.tables.routines[use.routine].declaration.to_int();
    try writer.print("= waiting {s}(", .{tree.strings.get(tree.declarations[declaration].name)});
    try write_arguments(story, writer, use.arguments, use.heap);
    try writer.writeAll(")\n");
}

/// A use's `arguments`, their texts and sets with their words in `heap`, between commas:
/// each as it prints, a text in quotes.
pub fn write_arguments(
    story: *const Story,
    writer: *std.Io.Writer,
    arguments: []const runtime.values.Value,
    heap: *const runtime.values.Heap,
) !void {
    var heap_copy = heap.*;
    const context: runtime.operators.Context = .{
        .heap = &heap_copy,
        .enums = &story.starting.enums_table,
    };
    for (arguments, 0..) |argument, place| {
        if (place > 0) try writer.writeAll(", ");
        switch (argument) {
            .text => |text| try writer.print("\"{s}\"", .{heap.text_bytes(text)}),
            .whole, .decimal, .truth, .set => {
                // A printed value is bounded by its own writer's end.
                var buffer: [256]u8 = undefined;
                var printed: std.Io.Writer = .fixed(&buffer);
                try runtime.operators.write_value(context, &printed, argument);
                try writer.writeAll(printed.buffered());
            },
            else => try writer.print("{t}", .{argument}),
        }
    }
}

/// `= menu`, then each option offered, `  1. Title #tag`, greyed ones marked.
fn write_menu(story: *const Story, writer: *std.Io.Writer) !void {
    try writer.writeAll("= menu\n");
    const menu = &story.run.menu;
    for (story.offered(), 1..) |offered, place| {
        const line = menu.lines[offered.title];
        try writer.print("  {d}. {s}{s}", .{
            place,
            if (offered.available) "" else "(greyed) ",
            menu.text_of(line.text),
        });
        for (menu.tags[line.tags.start..][0..line.tags.count]) |tag| {
            try writer.print(" #{s}", .{menu.text_of(tag)});
        }
        if (line.glue) try writer.writeAll(" \\");
        try writer.writeAll("\n");
    }
}

/// The German pack of the fixture's story, of its arena.
pub fn german_of(fixture: *Fixture) !*const Pack {
    const pack = try fixture.arena.create(Pack);
    pack.* = try fixture.load(try fixture.pack_bytes("de"));
    return pack;
}

/// A new story in the language of `pack`.
pub fn story_in(arena: std.mem.Allocator, fixture: *const Fixture, pack: ?*const Pack) !*Story {
    const story = try story_of(arena, fixture.linked, .unbound);
    try story.set_language(pack);
    return story;
}

/// Plays area `area_path` in both stories with the same picks: the hash of their states is
/// the same after each step, and what they offer has the same keys.
pub fn expect_same_states(
    left: *Story,
    right: *Story,
    area_path: []const u8,
    picks: []const u32,
) !void {
    const heap: runtime.values.Heap = .{ .words = &.{} };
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
