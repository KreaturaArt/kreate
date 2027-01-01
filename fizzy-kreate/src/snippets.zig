//! Pieces of script for a writer who doesn't know the words yet, and the files of a new story
//! (spec §11.6.9). Each links where it belongs, which the service's tests check
//! (service/snippets_test.zig); it is laid out as `kreate fmt` does.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// Where a snippet belongs.
pub const Home = enum {
    /// Beside an area, in a script.
    script,
    area,
    character,
    /// Among a cue's rows, where options stand too.
    cue,
    /// Among the structs of a data file's schema.
    schema,
};

pub const Snippet = struct {
    /// Of its command, `kreate.insert.NAME`.
    name: []const u8,
    title: []const u8,
    home: Home,
    text: []const u8,
};

pub const all = [_]Snippet{
    .{ .name = "area", .title = "Area", .home = .script, .text =
    \\area pier
    \\    cue arrive
    \\        | The sea is calm.
    \\    end cue
    \\end area
    },
    .{ .name = "cue", .title = "Cue", .home = .area, .text =
    \\cue look
    \\    | A boat comes in.
    \\end cue
    },
    .{ .name = "character", .title = "Character", .home = .script, .text =
    \\character wren
    \\    | Old Wren
    \\end character
    },
    .{ .name = "line", .title = "Spoken Line", .home = .cue, .text =
    \\wren: (dry) | You again.
    },
    .{ .name = "option", .title = "Option", .home = .cue, .text =
    \\do ? Ask about the boat
    \\    | She sails at nine.
    },
    .{ .name = "option_once", .title = "Option, Offered Once", .home = .cue, .text =
    \\do once ? Knock on the door
    \\    | Nobody answers.
    },
    .{ .name = "condition", .title = "Condition", .home = .cue, .text =
    \\if coins > 3: | You can pay for it.
    \\else: | You can't pay for it.
    },
    .{ .name = "variations", .title = "Variations", .home = .cue, .text =
    \\@stopping: | The pier is empty.
    \\else: | The pier is still empty.
    },
    .{ .name = "variable", .title = "Variable", .home = .script, .text =
    \\var coins = 3
    },
    .{ .name = "function", .title = "Function", .home = .script, .text =
    \\function is_rich = coins > 10
    },
    .{ .name = "answer", .title = "Answer to an Event", .home = .script, .text =
    \\actor gate "Gate"
    \\
    \\on enter(gate): pier
    },
    .{ .name = "template", .title = "Text Template", .home = .schema, .text =
    \\struct Card {
    \\    /// kreate: template CardText 120
    \\    /// The text below the picture, such as: Deals {damage} damage.
    \\    rules: bytes,
    \\
    \\    struct CardText {
    \\        /// What the card does to the one across from it.
    \\        damage: int,
    \\    }
    \\}
    },
};

/// A story that plays at once: `story.krt` of a new folder.
pub const story =
    \\// Each text and each option shows once in a visit. Play goes on with the next cue of the area
    \\// that has something to show.
    \\area start
    \\    cue arrive
    \\        | The last boat has left.
    \\
    \\        do ? Look around
    \\            | There is a light in the harbour office.
    \\
    \\        do ? Call for help
    \\            | Only the gulls answer.
    \\    end cue
    \\end area
    \\
;

/// A new script, which begins with the area `name`.
pub fn script_of(arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    assert(is_name(name));
    return std.fmt.allocPrint(arena,
        \\area {s}
        \\    cue arrive
        \\        | Something happens here.
        \\    end cue
        \\end area
        \\
    , .{name});
}

/// Whether `text` can be the name of a file and of its area, and of a story's folder.
pub fn is_name(text: []const u8) bool {
    if (text.len == 0 or text.len > 64 or std.ascii.isDigit(text[0])) return false;
    for (text) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    return true;
}

/// What goes into a text, and at which byte.
pub const Insertion = struct { offset: u32, text: []const u8 };

/// `snippet` at the caret, the byte `offset` of `text`: on the caret's line if there is nothing on
/// it yet, or else on one of its own below it. Its lines stand as far in as the caret's does.
pub fn insertion(
    arena: Allocator,
    text: []const u8,
    offset: usize,
    snippet: []const u8,
) Allocator.Error!Insertion {
    assert(offset <= text.len and snippet.len > 0);
    const start = if (std.mem.lastIndexOfScalar(u8, text[0..offset], '\n')) |end| end + 1 else 0;
    const end = std.mem.indexOfScalarPos(u8, text, offset, '\n') orelse text.len;
    const line = text[start..end];
    const indent = line[0 .. line.len - std.mem.trimStart(u8, line, " \t").len];
    const is_empty = std.mem.trim(u8, line, " \r").len == 0;
    // Behind the line's spaces, wherever among them the caret is.
    const at = if (is_empty) start + indent.len else start + std.mem.trimEnd(u8, line, "\r").len;
    var inserted: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, snippet, '\n');
    var is_first = is_empty;
    while (lines.next()) |own| {
        if (!is_first) try inserted.append(arena, '\n');
        if (!is_first and own.len > 0) try inserted.appendSlice(arena, indent);
        is_first = false;
        try inserted.appendSlice(arena, own);
    }
    assert(inserted.items.len >= snippet.len);
    return .{ .offset = @intCast(at), .text = inserted.items };
}

const testing = std.testing;

fn expect_inserted(text: []const u8, offset: usize, snippet: []const u8, whole: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const found = try insertion(arena, text, offset, snippet);
    const parts = .{ text[0..found.offset], found.text, text[found.offset..] };
    try testing.expectEqualStrings(whole, try std.mem.concat(arena, u8, &parts));
}

test "a snippet stands as far in as the caret's line" {
    try expect_inserted("", 0, "a\n    b\nc", "a\n    b\nc");
    try expect_inserted("x\n    \ny", 6, "a\n    b\n\nc", "x\n    a\n        b\n\n    c\ny");
    try expect_inserted("x\n    \ny", 3, "a\nb", "x\n    a\n    b\ny");
    const between = "    | One.\n    a\n    b\n    | Two.\n";
    try expect_inserted("    | One.\n    | Two.\n", 7, "a\nb", between);
    try expect_inserted("one", 3, "a", "one\na");
    try expect_inserted("one\r\ntwo", 1, "a", "one\na\r\ntwo");
}

test "names" {
    for ([_][]const u8{ "pier", "old_pier2", "P" }) |name| try testing.expect(is_name(name));
    for ([_][]const u8{ "", "2nd", "a b", "a/b", "ä", "a-b" }) |name| {
        try testing.expect(!is_name(name));
    }
}
