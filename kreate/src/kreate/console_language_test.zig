//! `language` in the console (console.zig, spec §11.4.3) on a story a game plays: the packs
//! are the game's, and a saved session begins in the language the story was in.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const console_module = @import("console.zig");
const kreate_testing = @import("testing.zig");
const languages = @import("languages.zig");
const story_module = @import("story.zig");

const Allocator = std.mem.Allocator;
const Console = console_module.Console;
const Pack = compiler.pack_image.Pack;
const Story = story_module.Story;

const script =
    \\area gate
    \\    cue c again
    \\        | Halt!
    \\        do again ? Leave
    \\            finish
    \\    end cue
    \\end area
    \\
;

/// A game's story, its console, and the German pack the game loaded.
const Bench = struct {
    story: *Story,
    console: *Console,
    german: *const Pack,
    out: std.Io.Writer.Allocating,

    fn init(bench: *Bench, arena: Allocator, directory: std.Io.Dir) !void {
        var fixture: compiler.pack_testing.Fixture = try .init_files(arena, &.{
            .{ .path = "story.krt", .bytes = script },
            .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\", \"fr\"] }\n" },
            .{
                .path = "story.ziggy-schema",
                .bytes = compiler.story_templates.manifest.schema,
            },
        });
        try fixture.translate("de", &.{ .{ "Halt!", &.{"Halt da!"} }, .{ "Leave", &.{"Gehen"} } });
        const bytes = try fixture.pack_bytes("de");
        bench.german = try kreate_testing.load_pack(arena, fixture.linked, bytes);
        bench.story = try kreate_testing.story_of(arena, fixture.linked, .unbound);
        bench.out = .init(arena);
        bench.console = try arena.create(Console);
        bench.console.init(.{
            .story = bench.story,
            .plays = .game,
            .folder = .of(testing.io, directory, ".", arena),
            .saved = try arena.alloc(u8, 64 * 1024),
            .packs = .{ .context = bench, .find_pack = find_pack },
            .out = &bench.out.writer,
        });
    }

    fn find_pack(context: *anyopaque, code: []const u8) ?*const Pack {
        const bench: *Bench = @ptrCast(@alignCast(context));
        return if (std.mem.eql(u8, code, "de")) bench.german else null;
    }

    /// Types `line`, and the game plays the step it started.
    fn type_line(bench: *Bench, line: []const u8) !void {
        try bench.out.writer.print("> {s}\n", .{line});
        const did = try bench.console.run_line(line);
        if (did == .acted and !bench.console.settled) _ = try bench.story.step();
    }
};

test "§11.4.3: the console of a game switches among its packs, and saves the first language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    var bench: Bench = undefined;
    try bench.init(arena, temporary.dir);
    // The game has set the player's language before the session begins.
    try bench.story.set_language(bench.german);
    bench.console.attach();
    try bench.type_line("start gate");
    try bench.type_line("language it");
    try bench.type_line("language fr");
    try bench.type_line("language en");
    try bench.story.set_language(bench.german);
    try bench.type_line("save-test german");
    bench.console.runner.packs = null;
    try bench.type_line("language de");
    try bench.type_line("language en");
    try testing.expectEqual(null, languages.code_of(bench.story));
    try testing.expectEqualStrings(
        \\> start gate
        \\ok
        \\| Halt da!
        \\  1 "Gehen"
        \\> language it
        \\'it' is no language of the story's
        \\> language fr
        \\there is no pack of the language 'fr'
        \\> language en
        \\  1 "Leave"
        \\game: language de
        \\  1 "Gehen"
        \\> save-test german
        \\saved tests/german.krtest
        \\> language de
        \\no language packs are given here
        \\> language en
        \\  1 "Leave"
        \\
    , bench.out.written());
    const path = "tests/german.krtest";
    const saved = try temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    try testing.expectEqualStrings(
        \\// german.krtest: a session saved with save-test (spec §11.4.3).
        \\
        \\language de
        \\
        \\start gate
        \\expect | Halt da!
        \\expect options: "Gehen"
        \\
        \\language en
        \\expect options: "Leave"
        \\
        \\language de
        \\expect options: "Gehen"
        \\
    , saved);
}
