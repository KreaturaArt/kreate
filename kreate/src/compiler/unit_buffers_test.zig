//! The unit's buffer lengths (`UnitLengths`) against the densest inputs measured: each needs
//! at most half of every buffer, so the lengths keep their margin of two, as
//! parser_buffers_test.zig checks for the parser's, and so does the image of each unit without
//! diagnostics (`unit_image.image_bytes_max`). The tests build with exactly these lengths.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const unit_module = @import("unit.zig");
const unit_tables = unit_module.unit_tables;
const unit_build_testing = @import("unit_build_testing.zig");
const unit_image = @import("unit_image.zig");

/// Lines that make the most records per byte of some buffer.
const dense_lines = [_][]const u8{
    "var a=1\n",
    "enum a:.b,.c,.d,.e,.f,.g\n",
    "enum a:.b\n",
    "function a=1\n",
    "function f(a,b,c,d,e)=1\n",
    "x=a.a.a.a.a.a\n",
    "x=a+a+a+a+a+a\n",
    "x=----a\n",
    "x=[a,a,a,a,a]\n",
    "x=[[[[]]]]\n",
    "x+a\n",
    "x+-a\n",
    "x=a and a and a\n",
    "x=f(a,a,a)\n",
    "x=@a(a,a)\n",
    "x=1.5\n",
    "x=\"s\"\n",
    "|\n",
    "|{a}{a}{a}{a}\n",
    "|{-a}{-a}\n",
    "|{@em:a/a/a/a/a/a}\n",
    "|{if a:{a}/{a}}\n",
    "|{@a()}{@a()}\n",
    "|a\n#a\n",
    "#{a}{a}\n",
    "#a\n",
    "///\n",
    "/// n\n",
    "cue a\nend cue\n",
    "do\n",
    "do ?\n",
    "say ?a\\\n",
    "with a,a,a,a,a,a\n",
    "needs a\n",
    "wants a\n",
    "on a:b\n",
    "on a:b or a or a or a\n",
    "on a(a,.b):a\n",
    "routine a\nend routine\n",
    "area a\nend area\n",
    "actor a \"b\"\n",
    "ask\ndo\nend ask\n",
    "a:(t)|\n",
    "a:|\n",
    "go a(b=1,c=1)\n",
    "go a\n",
    "finish\n",
    "if a:x=1\nelse:x=1\n",
    "if a:|\n",
    "f(a,a,a)\n",
    "@a(a)\n",
    "character a\n|a\nend character\n",
    "function f\nif a:1\nelse:1\nend function\n",
    "|{}\n",
    "x\n",
    "a b c d\n",
    "+\n",
    ",.b",
};

/// What a dense line is repeated after: the file's level, a cue, an option, a routine, a
/// line whose notes and tags follow, and an enum whose items follow.
const heads = [_][]const u8{
    "",
    "area a\ncue c\n",
    "area a\ncue c\ndo\n",
    "routine r\n",
    "routine r\n|a\n",
    "enum e:.a",
};

/// Pieces of lines, joined at random below.
const fragments = [_][]const u8{
    "a",
    "+",
    "-",
    "(",
    ")",
    "[",
    "]",
    ",",
    ".a",
    "@b",
    "1",
    "1.5",
    "=",
    "not",
    "f(",
    ":",
    "| ",
    "|{a}",
    "{a}",
    "{",
    "}",
    "/",
    "# t",
    "/// n",
    "do ?",
    "ask",
    "end",
    "cue",
    "area",
    "if",
    "else:",
    "go",
    "var",
    "enum",
    "with",
    "needs",
    "on",
    "routine",
    "function",
    "character",
    "\n",
    "\n",
    "    ",
    "{@em:a/a}",
    "a+a",
    "x+a",
    "actor",
    "\"s\"",
};

/// Builds `source` with exactly its buffer lengths; each count must stay within half.
fn expect_half_used(source: []const u8) !void {
    const unit = try unit_build_testing.build("a.krt", source);
    const lengths: unit_module.UnitLengths = .of(@intCast(source.len));
    const fields = [_]struct { []const u8, u64, u32 }{
        .{ "strings", unit.strings.count(), lengths.strings },
        .{ "string bytes", unit.strings.bytes.len, lengths.string_bytes },
        .{ "positions", unit.positions.len, lengths.positions },
        .{ "declarations", unit.declarations.len, lengths.declarations },
        .{ "references", unit.references.len, lengths.references },
        .{ "reference names", unit.reference_names.len, lengths.reference_names },
    };
    var ok = true;
    for (fields) |field| {
        if (2 * field[1] > field[2]) {
            std.debug.print("{s}: {d} of {d}\n", .{ field[0], field[1], field[2] });
            ok = false;
        }
    }
    inline for (unit_tables.tables) |table| {
        const count = @field(unit.tables, @tagName(table)).len;
        const length = lengths.tables.get(table);
        if (2 * count > length) {
            std.debug.print("{t}: {d} of {d}\n", .{ table, count, length });
            ok = false;
        }
    }
    // A story keeps only the images of units without diagnostics (story_import.zig).
    const image_bytes = unit_image.image_bytes(&unit);
    const image_bytes_max = unit_image.image_bytes_max(@intCast(source.len));
    if (unit.diagnostics.len == 0 and 2 * image_bytes > image_bytes_max) {
        std.debug.print("image bytes: {d} of {d}\n", .{ image_bytes, image_bytes_max });
        ok = false;
    }
    if (!ok) {
        std.debug.print("more than half used, {d} bytes:\n{s}\n", .{
            source.len,
            source[0..@min(source.len, 200)],
        });
        return error.TestUnexpectedResult;
    }
}

/// `line` repeated to `length` bytes, after `head`.
fn repeated(buffer: []u8, head: []const u8, line: []const u8, length: usize) []const u8 {
    assert(length <= buffer.len and head.len + line.len <= length);
    @memcpy(buffer[0..head.len], head);
    var used = head.len;
    while (used + line.len <= length) : (used += line.len) {
        @memcpy(buffer[used..][0..line.len], line);
    }
    return buffer[0..used];
}

test "a dense line, alone or repeated, uses at most half of each buffer" {
    var buffer: [unit_build_testing.source_bytes_max]u8 = undefined;
    for (dense_lines) |line| {
        try expect_half_used(line);
        for (heads) |head| {
            try expect_half_used(repeated(&buffer, head, line, head.len + line.len));
            try expect_half_used(repeated(&buffer, head, line, buffer.len));
        }
    }
}

test "random mixes of dense lines and fragments use at most half of each buffer" {
    var prng: std.Random.DefaultPrng = .init(0x756e_6974);
    const random = prng.random();
    var buffer: [unit_build_testing.source_bytes_max]u8 = undefined;
    const files = 300;
    for (0..files) |file| {
        const length_max = if (file % 4 == 0) 255 else buffer.len;
        const length = random.intRangeAtMost(usize, 1, length_max);
        const head = heads[random.uintLessThan(usize, heads.len)];
        @memcpy(buffer[0..head.len], head);
        var used = head.len;
        // Each piece is at least a byte, so the loop ends.
        while (used < length) {
            const piece = if (random.boolean())
                dense_lines[random.uintLessThan(usize, dense_lines.len)]
            else
                fragments[random.uintLessThan(usize, fragments.len)];
            if (used + piece.len > length) break;
            @memcpy(buffer[used..][0..piece.len], piece);
            used += piece.len;
        }
        if (used == 0) continue;
        try expect_half_used(buffer[0..used]);
    }
}
