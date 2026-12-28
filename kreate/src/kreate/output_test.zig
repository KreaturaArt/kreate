//! Printed lines (output.zig, spec §9): a test story's cue's `say` and `tag` rows, printed
//! in order and written out, a line each: `speaker (tone): text #tag {span} ^pause \`.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const core = @import("core");
const story_module = @import("story.zig");
const output_module = @import("output.zig");
const environment_module = @import("environment.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Output = output_module.Output;
const Environment = environment_module.Environment;
const Opcode = core.code.Opcode;

var output_memory: [256 * 1024]u8 align(8) = undefined;

/// The lines the first cue's `say` and `tag` rows print, written out, or the error a row
/// meets.
fn printed(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const story = try kreate_testing.story_from(arena, source, .unbound);
    var carver: @import("compiler").memory_carver.Carver = .init(&output_memory);
    var output: Output = .carve(&carver);
    var environment: Environment = .{ .story = story, .stream = &story.state.streams[0] };
    const tables = &story.linked.tables;
    const rows = tables.cues[0].rows;
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    for (tables.code_opcodes[rows.start..][0..rows.count], 0..) |byte, offset| {
        const operand = tables.code_operands[rows.start + offset];
        const result = switch (@as(Opcode, @fromBackingInt(@intCast(byte)))) {
            .say => output.say(&environment, operand),
            .tag => output.tag(&environment, operand),
            else => continue,
        };
        result catch |failure| {
            try writer.print("error {t}\n", .{failure});
            break;
        };
    }
    try write_lines(story, &output, writer);
    return text.written();
}

fn write_lines(story: *const Story, output: *const Output, writer: *std.Io.Writer) !void {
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

fn expect_printed(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const actual = try printed(arena_state.allocator(), source);
    try testing.expectEqualStrings(expected, actual);
}

test "lines are trimmed, runs of spaces become one, and an empty line goes with its tags" {
    try expect_printed(
        \\var day = 1
        \\area a
        \\    cue c
        \\        |   Lots    of   room.
        \\        | {""}
        \\        # dropped
        \\        | {if day > 1: again}
        \\        | Kept.
        \\        # kept
        \\    end cue
        \\end area
        \\
    ,
        \\Lots of room.
        \\Kept. #kept
        \\
    );
}

test "a form that prints nothing takes one space next to it" {
    try expect_printed(
        \\var day = 1
        \\var storm = false
        \\var times = 1
        \\area a
        \\    cue c
        \\        | The church bell rang {if day > 1: again}.
        \\        | The {if storm: drenched} ferryman waved.
        \\        | booth{if times > 1: , still}.
        \\        | {if storm: Rain} fell.
        \\        | The bell rang {if day == 1: again}.
        \\        | Wait {@pause(0.5)} here.
        \\    end cue
        \\end area
        \\
    ,
        \\The church bell rang.
        \\The ferryman waved.
        \\booth.
        \\fell.
        \\The bell rang again.
        \\Wait here. ^5:0.5
        \\
    );
}

test "values print as §9.5 says, and only the chosen choice is worked out" {
    try expect_printed(
        \\enum Spice: .saffron, .clove = 5, .mace = 2
        \\var coins = 3
        \\var weight = 1.5
        \\var known = [.saffron, .clove, .mace]
        \\area a
        \\    cue c
        \\        | {coins} coins, {weight} kg, {coins > 2}, {known}.
        \\        | {@plural(coins): one coin / {coins} coins}
        \\        | {if coins > 9: {1 / 0} / fine}
        \\        | {1 / 0}
        \\    end cue
        \\end area
        \\
    ,
        \\error DivisionByZero
        \\3 coins, 1.5 kg, true, saffron, mace, clove.
        \\3 coins
        \\fine
        \\
    );
}

test "spans, tags with inline logic, story tags and speakers with tones" {
    try expect_printed(
        \\# t: Dusk
        \\enum Style: .shake
        \\var who = "ned"
        \\character wren
        \\    | Wren
        \\end character
        \\area a
        \\    cue c
        \\        # s: x
        \\        wren: (sharp) | You're {@em: late}, {@style(.shake): so} late.
        \\        # w: {who}
        \\        | Narration.
        \\    end cue
        \\end area
        \\
    ,
        \\wren [Wren] (sharp) : You're late, so late. #t: Dusk #s: x #w: ned {7-11 } {13-15 shake}
        \\Narration.
        \\
    );
}

test "glue keeps a line's end and continues it, but not between two speakers" {
    try expect_printed(
        \\character wren
        \\    | Wren
        \\end character
        \\character oskar
        \\    | Oskar
        \\end character
        \\area a
        \\    cue c
        \\        | 'No.' \
        \\        | I didn't explain.
        \\        wren: | Herring \
        \\        oskar: | Fresh!
        \\    end cue
        \\end area
        \\
    ,
        \\error GlueBetweenSpeakers
        \\'No.'  \
        \\I didn't explain.
        \\wren [Wren] : Herring  \
        \\
    );
}
