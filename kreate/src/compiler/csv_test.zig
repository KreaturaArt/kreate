//! CSV (csv.zig): what is written, that it is read back the same, and how the files of
//! spreadsheets are read.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const csv = @import("csv.zig");

const Allocator = std.mem.Allocator;

fn write(arena: Allocator, rows: []const []const []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    for (rows) |cells| try csv.write_row(cells, &text.writer);
    return text.written();
}

/// The rows of `source`, a line each: `LINE: [CELL][CELL]`.
fn rows_of(arena: Allocator, source: []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    var diagnostic: kreate_data.Diagnostic = .{};
    var reader: csv.Reader = .init(arena, "de.csv", source, &diagnostic);
    while (reader.next() catch null) |row| {
        try text.writer.print("{d}: ", .{row.line});
        for (row.cells) |cell| try text.writer.print("[{s}]", .{cell});
        try text.writer.writeByte('\n');
    }
    if (diagnostic.line > 0) {
        try text.writer.print("{d}:{d}: {s}\n", .{
            diagnostic.line, diagnostic.column, diagnostic.message(),
        });
    }
    return text.written();
}

fn expect_rows(source: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try testing.expectEqualStrings(expected, try rows_of(arena_state.allocator(), source));
}

test "quotes, commas, line breaks and formulas are written so that they are read back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = try write(arena, &.{
        &.{ "a", "", "b c" },
        &.{ "one, two", "she said \"no\"", "up\ndown", " spaced " },
        &.{ "=1+1", "- Well, then.", "+", "@home", "'=1", "'tis", "'" },
    });
    try testing.expectEqualStrings("a,,b c\r\n" ++
        "\"one, two\",\"she said \"\"no\"\"\",\"up\ndown\",\" spaced \"\r\n" ++
        "'=1+1,\"'- Well, then.\",'+,'@home,''=1,'tis,'\r\n", text);
    try expect_rows(text,
        \\1: [a][][b c]
        \\2: [one, two][she said "no"][up
        \\down][ spaced ]
        \\4: [=1+1][- Well, then.][+][@home]['=1]['tis][']
        \\
    );
}

test "the files of spreadsheets" {
    // A byte order mark, '\r\n' in a cell too, and no line end at the last.
    try expect_rows("\xef\xbb\xbfa,b\r\n\"x\r\ny\",\"z\"\r\n\r\nc,", "1: [a][b]\n2: [x\ny][z]\n" ++
        "4: []\n5: [c][]\n");
    // Where the comma is the decimal sign.
    try expect_rows("a;b\n1,5;\"x;y\"\n", "1: [a][b]\n2: [1,5][x;y]\n");
    try expect_rows("\"a,b\"\tc\nd,e\tf\n", "1: [a,b][c]\n2: [d,e][f]\n");
    try expect_rows("", "");
    // A formula that lost its guard.
    try expect_rows("=1,-\n", "1: [=1][-]\n");
}

test "what breaks a rule is refused at its place" {
    try expect_rows("a,b\n\"x", "1: [a][b]\n2:1: a cell that doesn't end: no '\"' closes it\n");
    try expect_rows("a\"b\n", "1:2: a '\"' in a cell that doesn't start with one\n");
    try expect_rows("\"a\" b\n", "1:4: a cell goes on after the '\"' that ends it\n");
    const wide: [csv.cells_max]u8 = @splat(',');
    try expect_rows(&wide, "1:1: a row has at most 256 cells\n");
}

fn expect_kept(cells: []const []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // The first row says what the separator is.
    const text = try write(arena, &.{ &.{ "a", "b" }, cells });
    var diagnostic: kreate_data.Diagnostic = .{};
    var reader: csv.Reader = .init(arena, "de.csv", text, &diagnostic);
    _ = try reader.next();
    const row = (try reader.next()).?;
    try testing.expectEqual(cells.len, row.cells.len);
    for (cells, row.cells) |cell, again| {
        const expected = try std.mem.replaceOwned(u8, arena, cell, "\r\n", "\n");
        try testing.expectEqualStrings(expected, again);
    }
    try testing.expectEqual(null, try reader.next());
}

fn read_any(_: void, smith: *testing.Smith) anyerror!void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var buffer: [512]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    try expect_kept(&.{ text, "x", text });
    _ = try rows_of(arena_state.allocator(), text);
}

test "fuzz: any cell is written so that it is read back, and any bytes are read" {
    try testing.fuzz({}, read_any, .{});
}

test "many cells, without the fuzzer" {
    var random_state: std.Random.DefaultPrng = .init(0);
    const random = random_state.random();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var buffer: [10]u8 = undefined;
    for (0..20_000) |_| {
        defer _ = arena_state.reset(.retain_capacity);
        const text = buffer[0..random.uintAtMost(usize, buffer.len)];
        const alphabet = "\"\",;\t\r\n'=- a";
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        const middle = text.len / 2;
        try expect_kept(&.{ text[0..middle], text[middle..], text });
        _ = try rows_of(arena_state.allocator(), text);
    }
}
