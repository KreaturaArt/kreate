//! diagnostics.zig's tests: a file with errors in several blocks, written as
//! `path:line:column: message` lines in source order.

const std = @import("std");
const testing = std.testing;
const Parser = @import("parser.zig").Parser;
const diagnostics = @import("diagnostics.zig");
const testing_support = @import("parser_testing.zig");

test "errors in several blocks, one line each, in source order" {
    const source =
        \\var x = 1 +
        \\area market
        \\    cue greet
        \\        mara: (bark) | Woof.
        \\        | Café {a b}
        \\        do ? Knock\
        \\end area
        \\character wren
        \\    | Wren
        \\routine r
        \\    x = "abc
        \\    | ok
    ;
    var parser = try Parser.init(source, testing_support.static_storage.buffers());
    _ = try parser.parse_file();
    var buffer: [2048]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings(
        \\story.krt:2:1: expected an expression
        \\story.krt:3:5: no 'end cue' closes this cue
        \\story.krt:4:16: a tone can't be a keyword: write (@"bark") or another word
        \\story.krt:5:19: expected '}' after the expression
        \\story.krt:6:19: glue ('\' at the end) is for a text line or a 'say' title
        \\story.krt:8:1: no 'end character' closes this character
        \\story.krt:10:1: no 'end routine' closes this routine
        \\story.krt:11:9: the string isn't closed on its line
        \\
    , writer.buffered());
}

test "a place counts lines and code points from 1" {
    const source = "ab\nçd\n";
    const Place = diagnostics.Place;
    try testing.expectEqual(Place{ .line = 1, .column = 1 }, diagnostics.place_of(source, 0));
    try testing.expectEqual(Place{ .line = 2, .column = 2 }, diagnostics.place_of(source, 5));
    try testing.expectEqual(Place{ .line = 3, .column = 1 }, diagnostics.place_of(source, 7));
}

test "a file without errors writes nothing" {
    var parser = try Parser.init("var x = 1\n", testing_support.static_storage.buffers());
    _ = try parser.parse_file();
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings("", writer.buffered());
}
