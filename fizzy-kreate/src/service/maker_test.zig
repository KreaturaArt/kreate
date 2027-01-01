//! The files that a writer begins with (maker.zig), in a folder of the test's own.

const std = @import("std");
const testing = std.testing;
const Maker = @import("maker.zig").Maker;
const Making = @import("../boundary.zig").Making;
const snippets = @import("../snippets.zig");

const Bench = struct {
    arena: std.heap.ArenaAllocator,
    folder: testing.TmpDir,
    root: []const u8,
    maker: Maker,

    fn init(bench: *Bench) !void {
        bench.arena = .init(testing.allocator);
        bench.folder = testing.tmpDir(.{});
        const arena = bench.arena.allocator();
        bench.root = try bench.folder.dir.realPathFileAlloc(testing.io, ".", arena);
    }

    fn deinit(bench: *Bench) void {
        bench.folder.cleanup();
        bench.arena.deinit();
    }

    /// What is said, with a path as it is seen from the test's folder.
    fn make(bench: *Bench, making: Making, near: []const u8, name: []const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        const path = try std.fs.path.join(arena, &.{ bench.root, near });
        const has_made = bench.maker.make(testing.io, making, path, name);
        const said = try arena.dupe(u8, bench.maker.said());
        const is_path = std.mem.startsWith(u8, said, bench.root);
        try testing.expectEqual(has_made and making != .schemas, is_path);
        if (!is_path) return said;
        const inner = said[bench.root.len + 1 ..];
        std.mem.replaceScalar(u8, inner, '\\', '/');
        return inner;
    }

    fn read(bench: *Bench, path: []const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        return bench.folder.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    }
};

test "a new story, a script of it, and its schemas" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try testing.expectEqualStrings(
        "My Tale/story.krt",
        try bench.make(.story, "", "My Tale"),
    );
    try testing.expectEqualStrings(snippets.story, try bench.read("My Tale/story.krt"));
    try testing.expectEqualStrings(
        "there is a 'My Tale' already",
        try bench.make(.story, "", "My Tale"),
    );
    try testing.expectEqualStrings(
        "'My Tale' is a story already, which can't have another in it",
        try bench.make(.story, "My Tale", "other"),
    );

    const near = "My Tale/story.krt";
    try testing.expectEqualStrings(
        "My Tale/harbour/pier.krt",
        try bench.make(.script, near, "harbour/pier"),
    );
    const pier = try bench.read("My Tale/harbour/pier.krt");
    try testing.expect(std.mem.startsWith(u8, pier, "area pier\n"));
    // From a file of a level it is still the story's folder that counts.
    try testing.expectEqualStrings(
        "My Tale/inn.krt",
        try bench.make(.script, "My Tale/harbour/pier.krt", "inn.krt"),
    );
    try testing.expectEqualStrings(
        "wrote story.ziggy-schema, wrote cast.ziggy-schema, wrote snippets.ziggy-schema",
        try bench.make(.schemas, near, ""),
    );
    const again = try bench.make(.schemas, near, "");
    try testing.expect(std.mem.startsWith(u8, again, "kept story.ziggy-schema: it is there"));
}

test "what can't be made is refused, and nothing is written" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try testing.expect(!bench.maker.make(testing.io, .story, "", "tale"));
    try testing.expectEqualStrings("no folder is open", bench.maker.said());
    for ([_][]const u8{ "", ".hidden", "a/b", "..", "a\nb", "a ", "what?" }) |name| {
        const said = try bench.make(.story, "", name);
        try testing.expect(std.mem.startsWith(u8, said, "a folder can't be named '"));
    }
    _ = try bench.make(.story, "", "tale");
    _ = try bench.make(.script, "tale", "town/gate");
    const cases = [_][2][]const u8{
        .{ "", "a script has a name" },
        .{ "area", "'area' can't name an area" },
        .{ "true", "'true' can't name an area" },
        .{ "../gate", "'..' can't name an area" },
        .{ "town//gate", "'' can't name an area" },
        .{ "/gate", "'' can't name an area" },
        .{ "old-gate", "'old-gate' can't name an area" },
        .{ "tests/gate", "what is in 'tests' is no part of the story" },
        .{ "town", "there is a folder 'town'" },
        .{ "town/gate", "there is a 'town/gate.krt' already" },
    };
    for (cases) |case| {
        const said = try bench.make(.script, "tale", case[0]);
        errdefer std.debug.print("{s}: {s}\n", .{ case[0], said });
        try testing.expect(std.mem.startsWith(u8, said, case[1]));
    }
    try testing.expectEqualStrings(
        "only a story with a 'story.krt' has tool files",
        try bench.make(.schemas, "", ""),
    );
}
