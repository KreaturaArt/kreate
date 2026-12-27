//! diagnostics.zig's tests: a file with errors in several blocks, written as
//! `path:line:column: message` lines in source order.

const std = @import("std");
const testing = std.testing;
const diagnostics = @import("diagnostics.zig");
const Parser = @import("parser.zig").Parser;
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
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    var buffer: [2048]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings(
        \\story.krt:2:1: expected an expression
        \\story.krt:3:5: no 'end cue' closes this cue; it ends at 7:1
        \\story.krt:4:16: a tone can't be a keyword: write (@"bark") or another word
        \\story.krt:5:19: expected '}' after the expression
        \\story.krt:6:19: glue ('\' at the end) is for a text line or a 'say' title
        \\story.krt:8:1: no 'end character' closes this character; it ends at 10:1
        \\story.krt:10:1: no 'end routine' closes this routine; it ends at 12:9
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
    var parser = try testing_support.parser_for("var x = 1\n");
    _ = try parser.parse_file();
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings("", writer.buffered());
}

test "an error at a line token that isn't in its text stands at the token" {
    // Found by the oracle (M1.5): the unclosed `{` of a misplaced tag moved the error there.
    const source = "character pip\n    | Pip\n    actor \"Pip\"\n    # sho{s\nend character\n";
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "pip.krt");
    try testing.expectEqualStrings("pip.krt:4:5: a character holds 'actor', 'var' and 'on' " ++
        "lines, then cues, then 'end character'\n", writer.buffered());
}

test "a say title's error is placed as a say title is scanned" {
    // Glue is fine on a `say` title, so the unclosed `{` is the error, at its own column.
    const source =
        \\area a
        \\    cue b
        \\        say ? {if c: a \
        \\    end cue
        \\end area
    ;
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings(
        \\story.krt:3:15: inline logic isn't closed with '}' on its line
        \\
    , writer.buffered());
}

test "on line 1, columns count a byte order mark, as Zig's do (spec §2.1.7)" {
    const source = "\xef\xbb\xbfvar = 1\nvar y = +";
    var parser = try testing_support.parser_for(source);
    _ = try parser.parse_file();
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_errors(&writer, &parser.tree(), "story.krt");
    try testing.expectEqualStrings(
        "story.krt:1:6: expected a name\nstory.krt:2:9: expected an expression\n",
        writer.buffered(),
    );
}

test "a full buffer is one line for the file, naming what didn't fit" {
    var buffers = testing_support.static_storage.buffers(0);
    buffers.node_tags = buffers.node_tags[0..3];
    buffers.node_main_tokens = buffers.node_main_tokens[0..3];
    buffers.node_data = buffers.node_data[0..3];
    var parser = try Parser.init("var x = a + b\n", buffers);
    const failure = if (parser.parse_file()) |_| unreachable else |failure| failure;
    try testing.expectEqual(error.NodeBufferFull, failure);
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_buffer_full(&writer, "story.krt", failure);
    try testing.expectEqualStrings(
        "story.krt: too dense to read: it has more syntax nodes than a file of its size may\n",
        writer.buffered(),
    );
}

test "every message fits a unit's message length, with the longest closer place" {
    const unit_module = @import("unit.zig");
    const ast = @import("ast.zig");
    const tokenizer = @import("tokenizer.zig");
    const closer = "; it ends at 1048576:1048576";
    var longest: usize = 0;
    for (std.enums.values(ast.Error.Tag)) |tag| longest = @max(longest, tag.message().len);
    for (std.enums.values(tokenizer.InvalidReason)) |reason| {
        longest = @max(longest, reason.message().len);
    }
    // The tone hint names a keyword.
    var keyword_longest: usize = 0;
    for (@import("core").keywords.keywords) |word| {
        keyword_longest = @max(keyword_longest, word.len);
    }
    const hint = "a tone can't be a keyword: write (@\"\") or another word";
    longest = @max(longest, hint.len + keyword_longest);
    try testing.expect(longest + closer.len <= unit_module.message_bytes_max);
}
