//! Each of the plugin's snippets links where it belongs, and is laid out as `kreate fmt` has it;
//! and so are the files of a new story.

const std = @import("std");
const testing = std.testing;
const cli = @import("kreate_cli");
const kreate = @import("kreate");
const snippets = @import("../snippets.zig");

const File = kreate.File;
const Home = snippets.Home;

/// The files around a snippet that belongs in `home`, and what it reads.
fn files_with(arena: std.mem.Allocator, home: Home, name: []const u8) ![]const File {
    const snippet = for (&snippets.all) |*snippet| {
        if (std.mem.eql(u8, snippet.name, name)) break snippet;
    } else return error.TestUnexpectedResult;
    const mark = "\x00";
    const around: []const u8 = switch (home) {
        .script, .schema => mark ++ "\n",
        .area => "area here\n    " ++ mark ++ "\nend area\n",
        .character => "character here\n    | Here\n    " ++ mark ++ "\nend character\n",
        .cue => "area here\n    cue now\n        | Now.\n        " ++ mark ++
            "\n    end cue\nend area\n",
    };
    const offset = std.mem.indexOfScalar(u8, around, 0).?;
    const before = try std.mem.concat(arena, u8, &.{ around[0..offset], around[offset + 1 ..] });
    const found = try snippets.insertion(arena, before, offset, snippet.text);
    const whole = try std.mem.concat(arena, u8, &.{
        before[0..found.offset], found.text, before[found.offset..],
    });
    if (home == .schema) return arena.dupe(File, &.{
        .{ .path = "story.krt", .bytes = "var coins = 1\n" },
        .{ .path = "cards.ziggy", .bytes =
        \\{ "moth": .{ .rules = "Deals {damage} damage." } }
        \\
        },
        .{
            .path = "cards.ziggy-schema",
            .bytes = try std.mem.concat(arena, u8, &.{
                "/// kreate: enum CardKind\n$ = {:}Card\n\n", whole,
            }),
        },
    });
    const around_it = [_][2][]const u8{
        .{ "variable", "var coins = 3\n" },
        .{ "character", "character wren\n    | Old Wren\nend character\n" },
        .{ "area", "area pier\n    cue one\n        | One.\n    end cue\nend area\n" },
    };
    var others: []const u8 = "";
    for (around_it) |other| {
        if (std.mem.eql(u8, other[0], name)) continue;
        others = try std.mem.concat(arena, u8, &.{ others, other[1] });
    }
    return arena.dupe(File, &.{
        .{ .path = "others.krt", .bytes = others },
        .{ .path = "story.krt", .bytes = whole },
    });
}

fn expect_links(arena: std.mem.Allocator, files: []const File) !void {
    var needed: u64 = kreate.link_memory_bytes_before_link(files);
    const alignment = comptime std.mem.Alignment.fromByteUnits(kreate.alignment_max);
    for (0..2) |_| {
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
        const linking = kreate.link(files, memory, &needed) catch continue;
        if (!linking.failed()) return;
        var said: std.Io.Writer.Allocating = .init(arena);
        try linking.write_diagnostics(&said.writer);
        std.debug.print("{s}", .{said.written()});
        return error.TestUnexpectedResult;
    }
    unreachable;
}

test "every snippet links where it belongs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (&snippets.all) |*snippet| {
        errdefer std.debug.print("snippet {s}\n", .{snippet.name});
        const files = try files_with(arena, snippet.home, snippet.name);
        try expect_links(arena, files);
        try expect_laid_out(arena, files);
    }
}

/// What `kreate fmt` would change, it names.
fn expect_laid_out(arena: std.mem.Allocator, files: []const File) !void {
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    for (files) |file| {
        try folder.dir.writeFile(testing.io, .{ .sub_path = file.path, .data = file.bytes });
    }
    var said: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder.dir,
        .out = &said.writer,
        .err = &said.writer,
    };
    const status = cli.fmt(&context, &.{ "--check", "." });
    try testing.expectEqualStrings("", said.written());
    try testing.expectEqual(.ok, status);
}

test "a new story and a new script link" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const script = try snippets.script_of(arena, "market");
    const files = [_]File{
        .{ .path = "market.krt", .bytes = script },
        .{ .path = "story.krt", .bytes = snippets.story },
    };
    try expect_links(arena, &files);
    try expect_laid_out(arena, &files);
}
